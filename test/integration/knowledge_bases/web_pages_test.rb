# frozen_string_literal: true

require_relative '../../test_helper'

# Knowledge base Web pages: the tree page, folder / space (document) create,
# rename and delete, and the document view / edit / save panes. Moving and
# restoring entries are covered by entries_web_test.rb. In the team alice is
# a developer and writes the entries; bob is a member with global wiki
# read/write, carol a read-only contractor; outsider is in no team.
class KnowledgeBaseWebPagesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-kb-pages', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, carol => TeamRole::CONTRACTOR }
    )
  end
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-kb-outsider') }

  def kb = "/#{team.path}/kb"
  def unique(name) = "#{name}-#{SecureRandom.hex(3)}"
  def entry_id = response.parsed_body.dig('entry', 'id')

  def test_tree_page_children_and_search
    folder = IntegrationTests::Fixtures.kb_folder(team, name: unique('itest-kb-tree'), user: alice)
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-leaf'), user: alice)
    sign_in alice
    patch "#{kb}/entries/#{doc.id}/move", params: { target_parent_id: folder.id }, as: :json
    assert_response :success

    get "/#{team.path}/home/knowledge_base"
    assert_response :success
    assert_includes response.body, folder.name

    get "#{kb}/entries/#{folder.id}/children"
    assert_response :success
    assert_equal [ [ doc.id, doc.name, 'Document' ] ],
                 response.parsed_body.map { |e| [ e['id'], e['name'], e['entry_type'] ] }

    get "#{kb}/search", params: { q: doc.name }
    assert_response :success
    assert_equal [ doc.id ], response.parsed_body.map { |e| e['id'] }
  end

  def test_opening_search_hit_passes_the_words_postgres_stems_to_the_query
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-highlight'), user: alice)
    KnowledgeBases::DocService.new(team, alice).update(doc, content: 'The `deployment` is ready.')
    sign_in alice

    get "#{kb}/search", params: { q: 'deploy' }
    assert_response :success
    hit = response.parsed_body.find { |entry| entry['id'] == doc.id }
    assert_includes hit.fetch('headline'), '<mark>deployment</mark>'

    get "#{kb}/docs/#{doc.id}", params: { q: 'deploy' }
    assert_response :success
    assert_select '[data-search-highlight-include-code-value="true"]' do |elements|
      assert_equal [ [ 'deployment' ] ], JSON.parse(elements.first['data-search-highlight-terms-value'])
    end
  end

  def test_folder_create_rename_and_delete
    sign_in alice
    name = unique('itest-kb-folder')
    post "#{kb}/folders", params: { name:, parent_id: 0 }, as: :json
    assert_response :success
    folder = team.wiki_entries.find(entry_id)
    assert_equal [ 'Folder', name, alice.id ], [ folder.entry_type, folder.name, folder.creator_id ]

    post "#{kb}/folders", params: { name:, parent_id: 0 }, as: :json
    assert_response :unprocessable_entity, 'a same-named sibling is rejected'
    post "#{kb}/folders", params: { name: ' ', parent_id: 0 }, as: :json
    assert_response :unprocessable_entity

    patch "#{kb}/entries/#{folder.id}", params: { name: "#{name}-renamed" }, as: :json
    assert_response :success
    assert_equal "#{name}-renamed", folder.reload.name

    post "#{kb}/folders", params: { name: unique('itest-kb-child'), parent_id: folder.id }, as: :json
    assert_response :success
    child = team.wiki_entries.find(entry_id)
    assert_equal folder.id, child.parent_id

    delete "#{kb}/entries/#{folder.id}", as: :json
    assert_response :success, 'a folder is deleted together with its children'
    assert folder.reload.deleted_at.present?, 'deleted folders go to the recycle bin'
    assert_equal "#{name}-renamed", folder.deleted_path
    assert_equal folder.deleted_at, child.reload.deleted_at, 'the child is recycled in the same batch'
    assert_equal "#{name}-renamed / #{child.name}", child.deleted_path

    post "#{kb}/folders", params: { name: "#{name}-renamed", parent_id: 0 }, as: :json
    assert_response :success, 'a recycled name no longer blocks a new folder'
  end

  def test_document_create_edit_save_and_delete
    sign_in alice
    name = unique('itest-kb-doc')
    post "#{kb}/spaces", params: { name:, parent_id: 0 }, as: :json
    assert_response :success
    entry = team.wiki_entries.find(entry_id)
    assert_equal [ 'Document', name ], [ entry.entry_type, entry.name ]

    get "#{kb}/docs/#{entry.id}/edit"
    assert_response :success

    # Unsaved documents keep a draft that the editor restores
    put "#{kb}/docs/#{entry.id}", params: { content: 'itest draft body', draft: 1 }, as: :json
    assert_response :success
    get "#{kb}/docs/#{entry.id}/edit"
    assert_includes response.body, 'itest draft body'

    put "#{kb}/docs/#{entry.id}", params: { content: "# itest heading\n\nitest saved body", lock_version: entry.target.reload.lock_version }, as: :json
    assert_response :success
    assert_equal I18n.t('knowledge_base.messages.doc_saved'), response.parsed_body['message']

    get "#{kb}/docs/#{entry.id}"
    assert_response :success
    assert_includes response.body, 'itest saved body'

    put "#{kb}/docs/#{entry.id}", params: { content: 'x', draft: 1 }, as: :json
    assert_response :unprocessable_entity, 'saved documents take no drafts'

    patch "#{kb}/entries/#{entry.id}", params: { name: "#{name}-renamed" }, as: :json
    assert_response :success
    assert_equal "#{name}-renamed", entry.reload.name

    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    assert entry.reload.deleted_at.present?

    get "#{kb}/docs/#{entry.id}"
    assert_response :success, 'a recycled document stays previewable'
    get "#{kb}/docs/#{entry.id}/edit"
    assert_response :not_found
  end

  def test_stale_editor_keeps_the_winning_content
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-conflict'), user: alice)
    version = doc.target.lock_version
    sign_in alice
    get "#{kb}/docs/#{doc.id}/edit"
    assert_response :success
    assert_includes response.body, "data-kb-doc-edit-lock-version-value=\"#{version}\""

    put "#{kb}/docs/#{doc.id}", params: { content: 'winner', lock_version: version }, as: :json
    assert_response :success
    put "#{kb}/docs/#{doc.id}", params: { content: 'stale', lock_version: version }, as: :json
    assert_response :conflict
    assert_equal I18n.t('knowledge_base.errors.edit_conflict'), response.parsed_body['error']
    assert_equal 'winner', doc.target.reload.body
  end

  def test_members_can_edit_others_entries_but_cannot_delete_them
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-foreign'), user: alice)
    folder = IntegrationTests::Fixtures.kb_folder(team, name: unique('itest-kb-foreign-dir'), user: alice)

    sign_in bob
    get "#{kb}/docs/#{doc.id}"
    assert_response :success, 'members read team documents'

    patch "#{kb}/entries/#{folder.id}", params: { name: 'itest-renamed-by-bob' }, as: :json
    assert_response :success
    assert_equal 'itest-renamed-by-bob', folder.reload.name
    delete "#{kb}/entries/#{doc.id}", as: :json
    assert_response :unprocessable_entity
    put "#{kb}/docs/#{doc.id}", params: { content: 'itest overwritten by bob', lock_version: doc.target.reload.lock_version }, as: :json
    assert_response :success
    get "#{kb}/docs/#{doc.id}"
    assert_response :success
    assert_includes response.body, 'itest overwritten by bob'

    assert_nil doc.reload.deleted_at
  end

  def test_contractors_cannot_change_others_entries
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-readonly'), user: alice)
    folder = IntegrationTests::Fixtures.kb_folder(team, name: unique('itest-kb-readonly-dir'), user: alice)
    original_name = folder.name

    sign_in carol
    get "#{kb}/docs/#{doc.id}"
    assert_response :success

    patch "#{kb}/entries/#{folder.id}", params: { name: 'itest-renamed-by-carol' }, as: :json
    assert_response :unprocessable_entity
    delete "#{kb}/entries/#{doc.id}", as: :json
    assert_response :unprocessable_entity
    put "#{kb}/docs/#{doc.id}", params: { content: 'itest overwritten by carol', lock_version: doc.target.reload.lock_version }, as: :json
    assert_response :unprocessable_entity

    assert_equal [ original_name, nil ], [ folder.reload.name, doc.reload.deleted_at ]
    get "#{kb}/docs/#{doc.id}"
    refute_includes response.body, 'itest overwritten by carol'
  end

  def test_outsiders_are_rejected
    doc = IntegrationTests::Fixtures.kb_doc(team, name: unique('itest-kb-private'), user: alice)

    sign_in outsider
    get "/#{team.path}/home/knowledge_base"
    assert_response :forbidden
    get "#{kb}/docs/#{doc.id}"
    assert_response :forbidden
    post "#{kb}/folders", params: { name: 'itest-outsider-folder', parent_id: 0 }, as: :json
    assert_response :forbidden
    refute team.wiki_entries.exists?(name: 'itest-outsider-folder')
  end
end
