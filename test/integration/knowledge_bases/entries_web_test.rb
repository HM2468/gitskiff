# frozen_string_literal: true

require_relative '../../test_helper'

# Knowledge base tree operations that only the Web UI exposes: moving an
# entry between folders and restoring it from the recycle bin. alice
# (developer) writes the entries; bob (member) neither created them nor
# administers the team.
class KnowledgeBaseEntriesWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-kb-web', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end

  def kb = "/#{team.path}/kb"

  def test_search_finds_document_body_with_escaped_headline
    entry = doc('body-search')
    entry.target.update!(body: '<script>quasar</script>')
    sign_in alice
    get "#{kb}/search", params: { q: 'quasar' }, as: :json
    assert_response :success
    hit = response.parsed_body.find { |result| result['id'] == entry.id }
    assert hit
    assert_equal 'content', hit['match']
    assert_includes hit['headline'], '<mark>quasar</mark>'
    assert_not_includes hit['headline'], '<script>'
    assert_kind_of Array, hit['breadcrumb']
  end
  def doc(name) = IntegrationTests::Fixtures.kb_doc(team, name: "#{name}-#{SecureRandom.hex(3)}", user: alice)
  def folder(name) = IntegrationTests::Fixtures.kb_folder(team, name: "#{name}-#{SecureRandom.hex(3)}", user: alice)

  def test_move_a_document_into_a_folder_and_back_to_the_root
    entry = doc('itest-move-doc')
    target = folder('itest-move-target')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: target.id }, as: :json
    assert_response :success
    assert_equal target.id, response.parsed_body.dig('entry', 'parent_id')
    assert_equal target.id, entry.reload.parent_id

    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: 0 }, as: :json
    assert_response :success
    assert_equal 0, entry.reload.parent_id
  end

  def test_move_rejects_cycles_and_name_clashes
    outer = folder('itest-move-outer')
    inner = folder('itest-move-inner')

    sign_in alice
    patch "#{kb}/entries/#{inner.id}/move", params: { target_parent_id: outer.id }, as: :json
    assert_response :success

    patch "#{kb}/entries/#{outer.id}/move", params: { target_parent_id: inner.id }, as: :json
    assert_response :unprocessable_entity, 'a folder cannot move into its own subtree'
    assert_equal 0, outer.reload.parent_id

    patch "#{kb}/entries/#{outer.id}/move", params: { target_parent_id: outer.id }, as: :json
    assert_response :unprocessable_entity

    clash = IntegrationTests::Fixtures.kb_folder(team, name: inner.name, user: alice)
    patch "#{kb}/entries/#{clash.id}/move", params: { target_parent_id: outer.id }, as: :json
    assert_response :unprocessable_entity, 'a same-named sibling blocks the move'
    assert_equal 0, clash.reload.parent_id
  end

  def test_move_needs_write_permission
    entry = doc('itest-move-denied')
    target = folder('itest-move-denied-target')

    sign_in bob
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: target.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal 0, entry.reload.parent_id
  end

  def test_restore_a_deleted_document
    entry = doc('itest-restore-doc')

    sign_in alice
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    assert entry.reload.deleted_at.present?

    sign_in bob
    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :unprocessable_entity
    assert entry.reload.deleted_at.present?

    sign_in alice
    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    assert_nil entry.reload.deleted_at
  end

  def test_restore_falls_back_to_the_root_when_the_folder_is_gone
    entry = doc('itest-restore-orphan')
    parent = folder('itest-restore-parent')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success, 'the folder is empty once its only document is recycled'

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    entry.reload
    assert_nil entry.deleted_at
    assert_equal 0, entry.parent_id
  end
end
