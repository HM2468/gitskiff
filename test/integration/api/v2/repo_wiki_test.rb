# frozen_string_literal: true

require_relative '../../../test_helper'
require 'time'
require 'tempfile'

# Repo wiki: /namespaces/{namespace_path}/repos/{repo_path}/wiki/[...].
# The class shares one just-in-time repo in the demo team
# (TestCase.shared_fixture, Fixtures.create_repo auto-uniquified): read cases
# assert on one page seeded through the wiki service (Fixtures.wiki_page
# initialises the wiki on first use), write cases go through the API under
# test — each creates its own `itest-` page, kept for the cases that follow.
class RepoWikiIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  P = "#{R}/wiki/pages/{sort_id}"

  READ_OPERATIONS = %w[/wiki/pages /wiki/pages/{sort_id} /wiki/pages/{sort_id}/history /wiki/search].freeze

  # --- helpers -----------------------------------------------------------

  shared_fixture(:wiki_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-repo-wiki') }

  def base = repo_url("#{team_path}/#{wiki_repo.path}")

  # Reads and writes share the repo: write cases only touch the pages they
  # create (unique titles), never the fixture page.
  def sandbox = base

  def op(suffix) = "#{R}#{suffix}"

  # A pre-existing page as the API lists it; found by node id (the sort_id
  # used in page URLs).
  shared_fixture(:a_page) do
    node = IntegrationTests::Fixtures.wiki_page(wiki_repo, title: "itest-fixture-#{SecureRandom.hex(4)}",
                                                          content: 'itest fixture page')
    listed = api_get("#{base}/wiki/pages").tap { |r| assert_status 200, r }.json
    listed.find { |p| p['id'] == node.id } || flunk('fixture page missing from the wiki list')
  end

  # Creates a page through the API under test and yields it; the page is kept
  def with_page(content: 'itest content')
    resp = api_post("#{sandbox}/wiki/pages", { title: "itest-#{SecureRandom.hex(4)}", content: })
    assert_status 201, resp
    yield resp.json, resp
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

  def test_wiki_page_export_import_and_service_version_diff
    with_page(content: 'itest export before edit') do |page|
      url = "#{sandbox}/wiki/pages/#{page['id']}"
      edited = api_patch(url, { content: 'itest export after edit' })
      assert_status 200, edited

      wiki_space = wiki_repo.wiki_space
      versions = Repos::Wikis::VersionService.new(nil, alice, wiki_space, {}).versions.first
      assert_operator versions.size, :>=, 2
      version = Repos::Wikis::VersionService.new(nil, alice, wiki_space, {}).commit(versions.first[:version_id])
      assert version[:diffs].any? { |diff| diff[:cur_content].to_s.include?('after edit') }

      exported = Repos::Wikis::ExportService.new(
        nil, alice, wiki_space, wiki_title: page['name']
      ).export_markdown
      assert_equal 200, exported[:code]
      assert_includes File.read(exported[:file_path]), 'itest export after edit'

      tempfile = Tempfile.new([ 'itest-repo-wiki-import', '.md' ])
      tempfile.write('itest imported repo wiki page')
      tempfile.flush
      upload = ActionDispatch::Http::UploadedFile.new(
        tempfile:, filename: "itest-import-#{SecureRandom.hex(3)}.md", type: 'text/markdown'
      )
      Repos::Wikis::ImportService.new(nil, alice, wiki_space, file: upload).import
      imported = Repos::Wikis::ReadService.new(nil, alice, wiki_space).nodes
                                       .find_by!(name: File.basename(upload.original_filename, '.md'))
      imported_page = wiki_space.wiki.get_wiki_page(imported.git_path, sha: Gitskiff::Wiki::BRANCH, type: :blob)
      assert_includes imported_page.content, 'imported repo wiki page'
    ensure
      tempfile&.close!
    end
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
      assert_equal 'itest content', page['content']
      assert_includes resp.header('location').to_s, "/wiki/pages/#{page['id']}"

      url = "#{sandbox}/wiki/pages/#{page['id']}"
      renamed = api_patch(url, { title: "#{page['name']}-renamed" })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, P
      assert_equal "#{page['name']}-renamed", renamed.json['name']
      assert_equal 'itest content', renamed.json['content'], 'content is kept when omitted'

      rewritten = api_patch(url, { content: 'itest edited', last_updated_at: renamed.json['last_updated_at'] })
      assert_status 200, rewritten
      assert_equal 'itest edited', api_get(url).json['content']
    end
  end

  def test_stale_update_conflicts
    with_page do |page|
      url = "#{sandbox}/wiki/pages/#{page['id']}"
      stale = (Time.parse(page['last_updated_at']) - 3600).iso8601
      api_patch(url, { content: 'itest first edit' }).then { |r| assert_status 200, r }

      resp = api_patch(url, { content: 'itest second edit', last_updated_at: stale })
      assert_error resp, 409, 'conflict'
      assert_matches_spec resp, :patch, P
    end
  end

  def test_deleted_page_is_gone
    id = nil
    with_page { |page| id = page['id'] }
    assert_status 204, api_delete("#{sandbox}/wiki/pages/#{id}")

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
