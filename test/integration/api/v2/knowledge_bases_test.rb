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
      doc    = IntegrationTests::Fixtures.kb_doc(demo_team, name: itest_name).reload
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
    assert_equal 'false', resp.headers['x-has-more'] || resp.headers['X-Has-More']
    assert_matches_spec resp, :get, SEARCH
    assert_includes resp.json.map { |e| e['id'] }, entry['id'], 'q is case-insensitive'

    match = resp.json.find { |e| e['id'] == entry['id'] }
    assert_equal 'content', match['match']
    assert match.key?('headline')

    missing = api_get("#{base}/search")
    assert_error missing, 422, 'validation_failed'
    assert_matches_spec missing, :get, SEARCH
  end

  def test_show_doc
    resp = api_get("#{base}/docs/#{a_doc['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, DOC
    assert_equal a_doc, resp.json.except('content', 'lock_version')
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

  # The API delete is permanent: what the Web recycle bin already holds
  # under the folder goes with it.
  def test_folder_delete_takes_the_recycled_content_with_it
    with_entry(:folders) do |folder, _|
      doc = api_post("#{base}/docs", { name: itest_name, parent_id: folder['id'] })
      assert_status 201, doc
      entry      = demo_team.kb_entries.find(doc.json['id'])
      document_id = entry.target_id
      KnowledgeBases::EntryService.new(demo_team, alice).delete_document_entry(entry)
      assert entry.reload.deleted_at.present?, 'the document sits in the recycle bin'

      assert_equal 204, api_delete("#{base}/folders/#{folder['id']}").status
      refute demo_team.kb_entries.exists?(entry.id), 'the recycled document is purged with its folder'
      refute KbDocument.exists?(document_id), 'document content included'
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

  def test_document_versions_and_failed_content_saves_are_atomic
    with_entry(:docs, content: 'original') do |doc, _created|
      url = "#{base}/docs/#{doc['id']}"
      version = doc.fetch('lock_version')
      fresh = api_patch(url, { content: 'new body', lock_version: version, name: "#{doc['name']}-fresh" })
      assert_status 200, fresh
      assert_matches_spec fresh, :patch, DOC
      assert_operator fresh.json.fetch('lock_version'), :>, version

      stale = api_patch(url, { content: 'stale body', name: 'must not rename', lock_version: version })
      assert_error stale, 409, 'conflict'
      assert_matches_spec stale, :patch, DOC
      current = api_get(url).json
      assert_equal [ 'new body', "#{doc['name']}-fresh" ], current.values_at('content', 'name')

      invalid = api_patch(url, { content: 'x' * (KbDocument::MAX_BODY_BYTES + 1), name: 'must roll back' })
      assert_error invalid, 422, 'validation_failed'
      assert_matches_spec invalid, :patch, DOC
      assert_equal current, api_get(url).json

      bad_version = api_patch(url, { lock_version: 'not a number' })
      assert_error bad_version, 422, 'validation_failed'
      assert_matches_spec bad_version, :patch, DOC
    end
  end

  def test_oversized_create_rolls_back_document_and_entry
    name = itest_name
    invalid = api_post("#{base}/docs", { name:, content: 'x' * (KbDocument::MAX_BODY_BYTES + 1) })
    assert_error invalid, 422, 'validation_failed'
    assert_matches_spec invalid, :post, DOCS
    assert_not demo_team.kb_entries.exists?(name:)
    assert_not demo_team.kb_documents.exists?(title: name)
  end

  # Global knowledge base read makes both folders and documents visible to
  # members, including entries created by bob. API writes still require the
  # creator, so both kinds reach the write guard and answer 403.
  # The empty body changes nothing even if the check regressed; DELETE is
  # not probed on real data.
  def test_update_foreign_entry_is_forbidden
    folder = IntegrationTests::Fixtures.kb_folder(demo_team, name: itest_name, user: bob)
    resp = api_patch("#{base}/folders/#{folder.id}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, FOLDER

    doc = IntegrationTests::Fixtures.kb_doc(demo_team, name: itest_name, user: bob).reload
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
