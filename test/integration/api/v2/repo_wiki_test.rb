# frozen_string_literal: true

require_relative 'e2e_helper'
require 'time'

# Repo wiki: /namespaces/{namespace_path}/repos/{repo_path}/wiki/[...].
# Fixture: repo_full_path (API_E2E_REPO, readable, wiki enabled) for reads.
# Write tests run in sandbox_repo (API_E2E_SANDBOX_REPO, created on first
# use): each creates its own `e2e-` page and deletes it again.
class RepoWikiE2ETest < ApiE2E::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  P = "#{R}/wiki/pages/{sort_id}"

  READ_OPERATIONS = %w[/wiki/pages /wiki/pages/{sort_id} /wiki/pages/{sort_id}/history /wiki/search].freeze

  # --- helpers -----------------------------------------------------------

  def base = repo_url(repo_full_path)
  def sandbox = repo_url(sandbox_repo)

  def op(suffix) = "#{R}#{suffix}"

  def a_page
    self.class.cache[:a_page] ||= get("#{base}/wiki/pages").tap { |r| assert_status 200, r }
                                                           .json.find { |p| p['type'] == 'file' } ||
                                  skip('fixture repo has no wiki page')
  end

  # Creates an e2e page, yields it and always deletes it again
  def with_page(content: 'e2e content')
    resp = post("#{sandbox}/wiki/pages", { title: "e2e-#{Time.now.to_i}-#{rand(1000)}", content: })
    assert_status 201, resp
    page = resp.json
    yield page, resp
  ensure
    delete("#{sandbox}/wiki/pages/#{page['id']}") if page
  end

  # --- reads -------------------------------------------------------------

  def test_pages_list
    resp = get("#{base}/wiki/pages")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/wiki/pages')
    assert_kind_of Array, resp.json
  end

  def test_page_show_and_history
    resp = get("#{base}/wiki/pages/#{a_page['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, P
    assert_equal a_page['name'], resp.json['name']

    history = get("#{base}/wiki/pages/#{a_page['id']}/history")
    assert_status 200, history
    assert_matches_spec history, :get, "#{P}/history"
  end

  def test_page_unknown_id
    resp = get("#{base}/wiki/pages/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, P
  end

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      resp = get("#{base}#{suffix.sub('{sort_id}', '1')}", token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  # --- writes (API_E2E_ALLOW_WRITE=1) ------------------------------------

  def test_create_update_and_delete_page
    with_page do |page, resp|
      assert_matches_spec resp, :post, op('/wiki/pages')
      assert_equal 'e2e content', page['content']
      assert_includes resp.header('location').to_s, "/wiki/pages/#{page['id']}"

      url = "#{sandbox}/wiki/pages/#{page['id']}"
      renamed = patch(url, { title: "#{page['name']}-renamed" })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, P
      assert_equal "#{page['name']}-renamed", renamed.json['name']
      assert_equal 'e2e content', renamed.json['content'], 'content is kept when omitted'

      rewritten = patch(url, { content: 'e2e edited', last_updated_at: renamed.json['last_updated_at'] })
      assert_status 200, rewritten
      assert_equal 'e2e edited', get(url).json['content']
    end
  end

  def test_stale_update_conflicts
    with_page do |page|
      url = "#{sandbox}/wiki/pages/#{page['id']}"
      stale = (Time.parse(page['last_updated_at']) - 3600).iso8601
      patch(url, { content: 'e2e first edit' }).then { |r| assert_status 200, r }

      resp = patch(url, { content: 'e2e second edit', last_updated_at: stale })
      assert_error resp, 409, 'conflict'
      assert_matches_spec resp, :patch, P
    end
  end

  def test_deleted_page_is_gone
    id = nil
    with_page { |page| id = page['id'] }

    assert_error get("#{sandbox}/wiki/pages/#{id}"), 404, 'not_found'
    resp = delete("#{sandbox}/wiki/pages/#{id}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, P
  end

  def test_create_page_validation
    resp = post("#{sandbox}/wiki/pages", { content: 'no title' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, op('/wiki/pages')

    with_page do |page|
      resp = post("#{sandbox}/wiki/pages", { title: page['name'] })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, op('/wiki/pages')
    end
  end
end
