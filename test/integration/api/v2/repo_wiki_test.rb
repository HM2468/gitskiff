# frozen_string_literal: true

require_relative '../../../test_helper'
require 'time'

# Repo wiki: /namespaces/{namespace_path}/repos/{repo_path}/wiki/[...].
# Every case owns a just-in-time repo in the demo team (Fixtures.create_repo,
# auto-uniquified): read cases seed one page through the wiki service
# (Fixtures.wiki_page initialises the wiki on first use), write cases go
# through the API under test — each creates its own `e2e-` page and deletes
# it again.
class RepoWikiIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  P = "#{R}/wiki/pages/{sort_id}"

  READ_OPERATIONS = %w[/wiki/pages /wiki/pages/{sort_id} /wiki/pages/{sort_id}/history /wiki/search].freeze

  # --- helpers -----------------------------------------------------------

  def wiki_repo
    @wiki_repo ||= IntegrationTests::Fixtures.create_repo(demo_team, path: 'e2e-repo-wiki')
  end

  def base = repo_url("#{team_path}/#{wiki_repo.path}")

  # Reads and writes share the case's own repo — nothing is left behind by
  # another case (the database is rebuilt per run, the repo path uniquified).
  def sandbox = base

  def op(suffix) = "#{R}#{suffix}"

  # A pre-existing page as the API lists it; found by node id (the sort_id
  # used in page URLs).
  def a_page
    @a_page ||= begin
      node = IntegrationTests::Fixtures.wiki_page(wiki_repo, title: "e2e-fixture-#{SecureRandom.hex(4)}",
                                                            content: 'e2e fixture page')
      listed = api_get("#{base}/wiki/pages").tap { |r| assert_status 200, r }.json
      listed.find { |p| p['id'] == node.id } || flunk('fixture page missing from the wiki list')
    end
  end

  # Creates a page through the API under test, yields it and always deletes
  # it again
  def with_page(content: 'e2e content')
    resp = api_post("#{sandbox}/wiki/pages", { title: "e2e-#{SecureRandom.hex(4)}", content: })
    assert_status 201, resp
    page = resp.json
    yield page, resp
  ensure
    api_delete("#{sandbox}/wiki/pages/#{page['id']}") if page
  end

  # --- reads -------------------------------------------------------------

  def test_pages_list
    a_page # the fixture page initialises the wiki, so the list has a page
    resp = api_get("#{base}/wiki/pages")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/wiki/pages')
    assert_kind_of Array, resp.json
  end

  def test_page_show_and_history
    resp = api_get("#{base}/wiki/pages/#{a_page['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, P
    assert_equal a_page['name'], resp.json['name']

    history = api_get("#{base}/wiki/pages/#{a_page['id']}/history")
    assert_status 200, history
    assert_matches_spec history, :get, "#{P}/history"
  end

  def test_page_unknown_id
    resp = api_get("#{base}/wiki/pages/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, P
  end

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      resp = api_get("#{base}#{suffix.sub('{sort_id}', '1')}", token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  # --- writes (through the API under test) --------------------------------

  def test_create_update_and_delete_page
    with_page do |page, resp|
      assert_matches_spec resp, :post, op('/wiki/pages')
      assert_equal 'e2e content', page['content']
      assert_includes resp.header('location').to_s, "/wiki/pages/#{page['id']}"

      url = "#{sandbox}/wiki/pages/#{page['id']}"
      renamed = api_patch(url, { title: "#{page['name']}-renamed" })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, P
      assert_equal "#{page['name']}-renamed", renamed.json['name']
      assert_equal 'e2e content', renamed.json['content'], 'content is kept when omitted'

      rewritten = api_patch(url, { content: 'e2e edited', last_updated_at: renamed.json['last_updated_at'] })
      assert_status 200, rewritten
      assert_equal 'e2e edited', api_get(url).json['content']
    end
  end

  def test_stale_update_conflicts
    with_page do |page|
      url = "#{sandbox}/wiki/pages/#{page['id']}"
      stale = (Time.parse(page['last_updated_at']) - 3600).iso8601
      api_patch(url, { content: 'e2e first edit' }).then { |r| assert_status 200, r }

      resp = api_patch(url, { content: 'e2e second edit', last_updated_at: stale })
      assert_error resp, 409, 'conflict'
      assert_matches_spec resp, :patch, P
    end
  end

  def test_deleted_page_is_gone
    id = nil
    with_page { |page| id = page['id'] }

    assert_error api_get("#{sandbox}/wiki/pages/#{id}"), 404, 'not_found'
    resp = api_delete("#{sandbox}/wiki/pages/#{id}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, P
  end

  def test_create_page_validation
    resp = api_post("#{sandbox}/wiki/pages", { content: 'no title' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, op('/wiki/pages')

    with_page do |page|
      resp = api_post("#{sandbox}/wiki/pages", { title: page['name'] })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, op('/wiki/pages')
    end
  end
end
