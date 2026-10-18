# frozen_string_literal: true

require_relative 'e2e_helper'

# Team knowledge base: /teams/{team_namespace}/kb/entries|search|folders[/{id}]|docs[/{id}].
# Fixture: team_path (API_E2E_TEAM); the token needs the team:read scope
# (team:write for the write tests). Write tests create their own `e2e-`
# folder / doc at the root and delete them again.
class KnowledgeBasesE2ETest < ApiE2E::TestCase
  ENTRIES = '/teams/{team_namespace}/kb/entries'
  SEARCH  = '/teams/{team_namespace}/kb/search'
  FOLDERS = '/teams/{team_namespace}/kb/folders'
  FOLDER  = '/teams/{team_namespace}/kb/folders/{id}'
  DOCS    = '/teams/{team_namespace}/kb/docs'
  DOC     = '/teams/{team_namespace}/kb/docs/{id}'

  def base = "/teams/#{team_path}/kb"

  def root
    self.class.cache[:kb_root] ||= begin
      resp = get("#{base}/entries", per_page: 100)
      skip_if_insufficient_scope(resp)
      assert_status 200, resp
      resp.json
    end
  end

  def a_doc = root.find { |e| e['type'] == 'doc' } || skip("#{team_path} has no root document")

  def e2e_name = "e2e-#{Time.now.to_i}-#{rand(1000)}"

  # Creates an e2e entry (:folders / :docs), yields it and always deletes it again
  def with_entry(kind, **attrs)
    resp = post("#{base}/#{kind}", { name: e2e_name }.merge(attrs))
    assert_status 201, resp
    entry = resp.json
    yield entry, resp
  ensure
    delete("#{base}/#{kind}/#{entry['id']}") if entry
  end

  # --- reads -------------------------------------------------------------

  def test_list_root
    resp = get("#{base}/entries", per_page: 100)
    skip_if_insufficient_scope(resp)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, ENTRIES
    assert(resp.json.all? { |e| e['parent_id'].zero? })

    unpinned = resp.json.reject { |e| e['is_top'] }.map { |e| %w[folder doc attachment].index(e['type']) }
    assert_equal unpinned.sort, unpinned, 'folders, then docs, then attachments'
  end

  def test_list_filters_by_type
    root
    %w[folder doc attachment].each do |type|
      resp = get("#{base}/entries", type:, per_page: 100)
      assert_status 200, resp
      assert_equal root.select { |e| e['type'] == type }.map { |e| e['id'] }, resp.json.map { |e| e['id'] }
    end
  end

  def test_list_folder_children
    folder = root.find { |e| e['type'] == 'folder' } or skip("#{team_path} has no root folder")
    resp = get("#{base}/entries", parent_id: folder['id'], per_page: 100)
    assert_status 200, resp
    assert_matches_spec resp, :get, ENTRIES
    assert(resp.json.all? { |e| e['parent_id'] == folder['id'] })
  end

  def test_list_rejects_invalid_params
    root
    { { type: 'bogus' } => 'type', { parent_id: 'x' } => 'parent_id' }.each do |query, key|
      resp = get("#{base}/entries", **query)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', key)
      assert_matches_spec resp, :get, ENTRIES
    end
    assert_error get("#{base}/entries", parent_id: 999_999_999), 404, 'not_found'
  end

  def test_search
    entry = root.first or skip("#{team_path} has an empty knowledge base")
    resp = get("#{base}/search", q: entry['name'].upcase, per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, SEARCH
    assert_includes resp.json.map { |e| e['id'] }, entry['id'], 'q is case-insensitive'

    missing = get("#{base}/search")
    assert_error missing, 422, 'validation_failed'
    assert_matches_spec missing, :get, SEARCH
  end

  def test_show_doc
    resp = get("#{base}/docs/#{a_doc['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, DOC
    assert_equal a_doc, resp.json.except('content')
    assert_kind_of String, resp.json['content']
  end

  def test_show_unknown_or_non_doc
    root
    resp = get("#{base}/docs/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, DOC

    folder = root.find { |e| e['type'] == 'folder' } or return
    assert_error get("#{base}/docs/#{folder['id']}"), 404, 'not_found'
  end

  def test_endpoints_require_valid_token
    { "#{base}/entries" => ENTRIES, "#{base}/search?q=a" => SEARCH, "#{base}/docs/1" => DOC }.each do |path, template|
      resp = get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_unknown_team_answers_not_found
    root
    assert_error get('/teams/no-such-team-e2e/kb/entries'), 404, 'not_found'
    foreign = ENV['API_E2E_FOREIGN_TEAM'] or skip('API_E2E_FOREIGN_TEAM not set')
    assert_error get("/teams/#{foreign}/kb/entries"), 404, 'not_found'
  end

  # --- writes ------------------------------------------------------------

  def test_folder_lifecycle
    with_entry(:folders) do |folder, created|
      assert_matches_spec created, :post, FOLDERS
      assert_equal "#{folder['id']}", created.header('location').to_s.split('/').last
      assert_equal [ 'folder', 0, user_path ], [ folder['type'], folder['parent_id'], folder.dig('creator', 'username') ]

      url = "#{base}/folders/#{folder['id']}"
      renamed = patch(url, { name: "#{folder['name']}-renamed" })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, FOLDER
      assert_equal "#{folder['name']}-renamed", renamed.json['name']
      assert_error patch(url, { parent_id: folder['id'] }), 422, 'validation_failed'

      with_entry(:docs, parent_id: folder['id']) do |doc|
        assert_equal folder['id'], doc['parent_id']
        not_empty = delete(url)
        assert_error not_empty, 422, 'validation_failed'
        assert_matches_spec not_empty, :delete, FOLDER
      end

      deleted = delete(url)
      assert_equal 204, deleted.status
      assert_error patch(url, { name: 'x' }), 404, 'not_found'
    end
  end

  def test_doc_lifecycle
    with_entry(:docs, content: "# e2e\n\ncreated") do |doc, created|
      assert_matches_spec created, :post, DOCS
      assert_equal "# e2e\n\ncreated", doc['content']

      url = "#{base}/docs/#{doc['id']}"
      patched = patch(url, { content: 'edited' })
      assert_status 200, patched
      assert_matches_spec patched, :patch, DOC
      assert_equal [ doc['name'], 'edited' ], patched.json.values_at('name', 'content'), 'keys not sent stay unchanged'
      assert_equal 'edited', get(url).json['content']

      deleted = delete(url)
      assert_equal 204, deleted.status
      assert_error get(url), 404, 'not_found'
      assert_empty get("#{base}/search", q: doc['name']).json, 'gone from search'
    end
  end

  # Writes are creator-only. The empty body changes nothing even if the check
  # regressed; DELETE is not probed on real data.
  def test_update_foreign_entry_is_forbidden
    foreign = root.find { |e| %w[folder doc].include?(e['type']) && e.dig('creator', 'username') != user_path } or
              skip("#{team_path} has no root folder / doc by another user")

    kind, template = foreign['type'] == 'folder' ? [ :folders, FOLDER ] : [ :docs, DOC ]
    resp = patch("#{base}/#{kind}/#{foreign['id']}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, template
  end

  def test_create_validation
    [ [ :folders, FOLDERS ], [ :docs, DOCS ] ].each do |kind, template|
      blank = post("#{base}/#{kind}", { name: '' })
      assert_error blank, 422, 'validation_failed'
      assert_matches_spec blank, :post, template

      assert_error post("#{base}/#{kind}", { name: e2e_name, parent_id: -1 }), 422, 'validation_failed'
      assert_error post("#{base}/#{kind}", { name: e2e_name, parent_id: 999_999_999 }), 404, 'not_found'
    end
  end
end
