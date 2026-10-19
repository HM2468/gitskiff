# frozen_string_literal: true

require_relative '../../../test_helper'

# Team knowledge base: /teams/{team_namespace}/kb/entries|search|folders[/{id}]|docs[/{id}].
# In-process against the demo team; the default token (alice, every scope)
# covers the read and the write endpoints alike. Read cases seed a root
# folder + document just-in-time through the KB services (git-backed via
# Gitaly); write cases create and delete their own `itest-` entries at the
# root through the API under test.
class KnowledgeBasesIntegrationTest < IntegrationTests::TestCase
  ENTRIES = '/teams/{team_namespace}/kb/entries'
  SEARCH  = '/teams/{team_namespace}/kb/search'
  FOLDERS = '/teams/{team_namespace}/kb/folders'
  FOLDER  = '/teams/{team_namespace}/kb/folders/{id}'
  DOCS    = '/teams/{team_namespace}/kb/docs'
  DOC     = '/teams/{team_namespace}/kb/docs/{id}'

  def base = "/teams/#{team_path}/kb"

  # Unique per creation: cases are non-transactional (the database persists
  # across cases within a run) and KB names must be unique per directory.
  def itest_name = "itest-#{SecureRandom.hex(4)}"

  # A root folder + a root document for the read cases, built through the
  # same services the Web UI uses — never another case's leftovers.
  def kb_board
    @kb_board ||= begin
      folder = IntegrationTests::Fixtures.kb_folder(demo_team, name: itest_name)
      doc    = IntegrationTests::Fixtures.kb_doc(demo_team, name: itest_name).reload.wiki_entry
      { folder:, doc: }
    end
  end

  def root
    kb_board
    @root ||= begin
      resp = api_get("#{base}/entries", per_page: 100)
      assert_status 200, resp
      resp.json
    end
  end

  def a_doc    = root.find { |e| e['type'] == 'doc' } || flunk("#{team_path} has no root document")
  def a_folder = root.find { |e| e['type'] == 'folder' } || flunk("#{team_path} has no root folder")

  # Creates an entry (:folders / :docs), yields it and always deletes it again
  def with_entry(kind, **attrs)
    resp = api_post("#{base}/#{kind}", { name: itest_name }.merge(attrs))
    assert_status 201, resp
    entry = resp.json
    yield entry, resp
  ensure
    api_delete("#{base}/#{kind}/#{entry['id']}") if entry
  end

  # --- reads -------------------------------------------------------------

  def test_list_root
    kb_board
    resp = api_get("#{base}/entries", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, ENTRIES
    assert(resp.json.all? { |e| e['parent_id'].zero? })

    unpinned = resp.json.reject { |e| e['is_top'] }.map { |e| %w[folder doc attachment].index(e['type']) }
    refute_empty unpinned, 'the board creates a root folder and a root document'
    assert_equal unpinned.sort, unpinned, 'folders, then docs, then attachments'
  end

  def test_list_filters_by_type
    root
    %w[folder doc attachment].each do |type|
      resp = api_get("#{base}/entries", type:, per_page: 100)
      assert_status 200, resp
      assert_equal root.select { |e| e['type'] == type }.map { |e| e['id'] }, resp.json.map { |e| e['id'] }
    end
  end

  def test_list_folder_children
    folder = a_folder
    child = api_post("#{base}/docs", { name: itest_name, parent_id: folder['id'] })
    assert_status 201, child

    resp = api_get("#{base}/entries", parent_id: folder['id'], per_page: 100)
    assert_status 200, resp
    assert_matches_spec resp, :get, ENTRIES
    assert(resp.json.all? { |e| e['parent_id'] == folder['id'] })
    assert_includes resp.json.map { |e| e['id'] }, child.json['id'], 'the child document is listed'
  end

  def test_list_rejects_invalid_params
    { { type: 'bogus' } => 'type', { parent_id: 'x' } => 'parent_id' }.each do |query, key|
      resp = api_get("#{base}/entries", **query)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', key)
      assert_matches_spec resp, :get, ENTRIES
    end
    assert_error api_get("#{base}/entries", parent_id: 999_999_999), 404, 'not_found'
  end

  def test_search
    entry = a_doc
    resp = api_get("#{base}/search", q: entry['name'].upcase, per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, SEARCH
    assert_includes resp.json.map { |e| e['id'] }, entry['id'], 'q is case-insensitive'

    missing = api_get("#{base}/search")
    assert_error missing, 422, 'validation_failed'
    assert_matches_spec missing, :get, SEARCH
  end

  def test_show_doc
    resp = api_get("#{base}/docs/#{a_doc['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, DOC
    assert_equal a_doc, resp.json.except('content')
    assert_kind_of String, resp.json['content']
  end

  def test_show_unknown_or_non_doc
    resp = api_get("#{base}/docs/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, DOC

    assert_error api_get("#{base}/docs/#{a_folder['id']}"), 404, 'not_found'
  end

  def test_endpoints_require_valid_token
    { "#{base}/entries" => ENTRIES, "#{base}/search?q=a" => SEARCH, "#{base}/docs/1" => DOC }.each do |path, template|
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_unknown_team_answers_not_found
    assert_error api_get('/teams/no-such-team-itest/kb/entries'), 404, 'not_found'
    # A team alice does not belong to (owned by the seeded admin): existence
    # must stay hidden, so it answers 404 just like an unknown path.
    assert_error api_get("/teams/#{foreign_team.path}/kb/entries"), 404, 'not_found'
  end

  # --- writes ------------------------------------------------------------

  def test_folder_lifecycle
    with_entry(:folders) do |folder, created|
      assert_matches_spec created, :post, FOLDERS
      assert_equal "#{folder['id']}", created.header('location').to_s.split('/').last
      assert_equal [ 'folder', 0, user_path ], [ folder['type'], folder['parent_id'], folder.dig('creator', 'username') ]

      url = "#{base}/folders/#{folder['id']}"
      renamed = api_patch(url, { name: "#{folder['name']}-renamed" })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, FOLDER
      assert_equal "#{folder['name']}-renamed", renamed.json['name']
      assert_error api_patch(url, { parent_id: folder['id'] }), 422, 'validation_failed'

      with_entry(:docs, parent_id: folder['id']) do |doc|
        assert_equal folder['id'], doc['parent_id']
        not_empty = api_delete(url)
        assert_error not_empty, 422, 'validation_failed'
        assert_matches_spec not_empty, :delete, FOLDER
      end

      deleted = api_delete(url)
      assert_equal 204, deleted.status
      assert_error api_patch(url, { name: 'x' }), 404, 'not_found'
    end
  end

  def test_doc_lifecycle
    with_entry(:docs, content: "# itest\n\ncreated") do |doc, created|
      assert_matches_spec created, :post, DOCS
      assert_equal "# itest\n\ncreated", doc['content']

      url = "#{base}/docs/#{doc['id']}"
      patched = api_patch(url, { content: 'edited' })
      assert_status 200, patched
      assert_matches_spec patched, :patch, DOC
      assert_equal [ doc['name'], 'edited' ], patched.json.values_at('name', 'content'), 'keys not sent stay unchanged'
      assert_equal 'edited', api_get(url).json['content']

      deleted = api_delete(url)
      assert_equal 204, deleted.status
      assert_error api_get(url), 404, 'not_found'
      assert_empty api_get("#{base}/search", q: doc['name']).json, 'gone from search'
    end
  end

  # Visibility of another member's entries differs by kind (seeded roles
  # carry no global doc-read capability): a folder is private to its
  # creator, so the API hides it entirely (404 — the creator-only write
  # guard is never reached), while a document is readable and the write
  # guard answers 403. Both created by bob (Member: documents read-write).
  # The empty body changes nothing even if the check regressed; DELETE is
  # not probed on real data.
  def test_update_foreign_entry_is_forbidden
    folder = IntegrationTests::Fixtures.kb_folder(demo_team, name: itest_name, user: bob)
    resp = api_patch("#{base}/folders/#{folder.id}", {})
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, FOLDER

    doc = IntegrationTests::Fixtures.kb_doc(demo_team, name: itest_name, user: bob).reload.wiki_entry
    resp = api_patch("#{base}/docs/#{doc.id}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, DOC
  end

  def test_create_validation
    [ [ :folders, FOLDERS ], [ :docs, DOCS ] ].each do |kind, template|
      blank = api_post("#{base}/#{kind}", { name: '' })
      assert_error blank, 422, 'validation_failed'
      assert_matches_spec blank, :post, template

      assert_error api_post("#{base}/#{kind}", { name: itest_name, parent_id: -1 }), 422, 'validation_failed'
      assert_error api_post("#{base}/#{kind}", { name: itest_name, parent_id: 999_999_999 }), 404, 'not_found'
    end
  end
end
