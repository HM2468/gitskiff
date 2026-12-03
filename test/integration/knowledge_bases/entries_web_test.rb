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
    entry.target.update!(body: 'quasar <script>alert(1)</script>')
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
    assert_equal entry.name, entry.deleted_path, 'a root entry records its own name as the path'

    sign_in bob
    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :unprocessable_entity
    assert entry.reload.deleted_at.present?

    sign_in alice
    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    assert_nil entry.reload.deleted_at
    assert_nil entry.deleted_path
  end

  # The parent is in the recycle bin: restoring the document brings the
  # parent back first — the same folder, not a new one — and puts the
  # document back in it.
  def test_restore_brings_back_a_recycled_parent_on_the_recorded_path
    entry = doc('itest-restore-orphan')
    parent = folder('itest-restore-parent')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    assert_equal "#{parent.name} / #{entry.name}", entry.reload.deleted_path
    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    assert_nil parent.reload.deleted_at, 'the parent is restored too'
    assert_equal [ parent.id, nil ], [ entry.reload.parent_id, entry.deleted_at ]
  end

  # The parent is gone for good: its name on the recorded path is recreated.
  def test_restore_rebuilds_a_purged_parent_from_the_recorded_path
    entry = doc('itest-restore-purged')
    parent = folder('itest-restore-purged-parent')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    parent_name = parent.name
    parent.destroy!

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    rebuilt = team.wiki_entries.find(entry.reload.parent_id)
    assert_equal [ 'Folder', parent_name, 0, alice.id ], [ rebuilt.entry_type, rebuilt.name, rebuilt.parent_id, rebuilt.creator_id ]
    assert_nil entry.deleted_at
  end

  # An older recycled folder of the same name exists: the document goes back
  # into its own folder, not the namesake.
  def test_restore_picks_the_entries_own_folder_among_recycled_namesakes
    entry = doc('itest-restore-namesake')
    old   = folder('itest-restore-namesake-folder')

    sign_in alice
    delete "#{kb}/entries/#{old.id}", as: :json
    assert_response :success
    newer = IntegrationTests::Fixtures.kb_folder(team, name: old.name, user: alice)
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: newer.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    delete "#{kb}/entries/#{newer.id}", as: :json
    assert_response :success

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    assert_nil newer.reload.deleted_at, 'its own folder is restored'
    assert_equal newer.id, entry.reload.parent_id
    assert old.reload.deleted_at.present?, 'the older namesake stays in the recycle bin'
  end

  # A live folder took the recorded name meanwhile: the entry still goes to
  # its own folder, which comes back renamed rather than merging into the
  # namesake.
  def test_restore_keeps_the_own_folder_under_a_live_namesake
    old   = folder('itest-namesake-live')
    entry = doc('itest-namesake-live-doc')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: old.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{old.id}", as: :json
    assert_response :success
    newer = IntegrationTests::Fixtures.kb_folder(team, name: old.name, user: alice)

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    old.reload
    assert_nil old.deleted_at, 'its own folder is back'
    assert_match(/\A#{Regexp.escape(newer.name)}_restore_\d+\z/, old.name)
    assert_equal old.id, entry.reload.parent_id
    assert_equal [ newer.name, 0 ], [ newer.reload.name, team.wiki_entries.without_deleted.where(parent_id: newer.id).count ], 'the namesake stays as it is'
  end

  # Restoring the inner folder first (with its own batch) brings the outer
  # one back as a container; restoring the outer one afterwards changes
  # nothing, and the item recycled on its own still lands in place.
  def test_restore_order_does_not_change_the_tree
    parent  = folder('itest-order-parent')
    child   = IntegrationTests::Fixtures.kb_folder(team, name: 'itest-order-child', user: alice)
    leaf    = doc('itest-order-leaf')
    earlier = doc('itest-order-earlier')

    sign_in alice
    # parent { child { leaf }, earlier }
    { child => parent, earlier => parent, leaf => child }.each do |entry, target|
      patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: target.id }, as: :json
      assert_response :success
    end
    delete "#{kb}/entries/#{earlier.id}", as: :json
    assert_response :success
    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success
    assert earlier.reload.deleted_at != parent.deleted_at, 'earlier is in the bin on its own'

    put "#{kb}/entries/#{child.id}/restore", as: :json
    assert_response :success
    assert_nil parent.reload.deleted_at, 'the outer folder is back as a container'
    assert_equal [ parent.id, nil ], [ child.reload.parent_id, child.deleted_at ]
    assert_equal [ child.id, nil ], [ leaf.reload.parent_id, leaf.deleted_at ]
    assert earlier.reload.deleted_at.present?

    put "#{kb}/entries/#{parent.id}/restore", as: :json
    assert_response :success, 'an already live folder is a no-op'
    assert earlier.reload.deleted_at.present?
    put "#{kb}/entries/#{earlier.id}/restore", as: :json
    assert_response :success
    assert_equal [ parent.id, nil ], [ earlier.reload.parent_id, earlier.deleted_at ]
  end

  # No recorded path (recycled before the column existed): the root.
  def test_restore_without_a_recorded_path_goes_to_the_root
    entry = doc('itest-restore-legacy')
    parent = folder('itest-restore-legacy-parent')

    sign_in alice
    patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
    assert_response :success
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    parent.destroy!
    entry.reload.update!(deleted_path: nil)

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    assert_equal [ 0, nil ], [ entry.reload.parent_id, entry.deleted_at ]
  end

  def test_restore_renames_on_a_clash_with_a_live_sibling
    entry = doc('itest-restore-clash')

    sign_in alice
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    twin = IntegrationTests::Fixtures.kb_doc(team, name: entry.name, user: alice)

    put "#{kb}/entries/#{entry.id}/restore", as: :json
    assert_response :success
    entry.reload
    assert_nil entry.deleted_at
    assert_match(/\A#{Regexp.escape(twin.name)}_restore_\d+\z/, entry.name)
    assert_equal entry.name, entry.target.title, 'the document title follows the entry name'
    assert_nil twin.reload.deleted_at
  end

  def test_deleting_a_folder_recycles_its_tree_and_restoring_brings_it_back
    parent  = folder('itest-tree-parent')
    child   = IntegrationTests::Fixtures.kb_folder(team, name: 'itest-tree-child', user: alice)
    leaf    = doc('itest-tree-leaf')
    loose   = doc('itest-tree-loose')
    earlier = doc('itest-tree-earlier')

    sign_in alice
    [ child, leaf, earlier ].each do |entry|
      patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
      assert_response :success
    end
    patch "#{kb}/entries/#{loose.id}/move", params: { target_parent_id: child.id }, as: :json
    assert_response :success
    # Recycled on its own before the folder: not part of the folder's batch
    delete "#{kb}/entries/#{earlier.id}", as: :json
    assert_response :success

    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success, 'a folder with a tree in it is deleted'
    parent.reload
    assert_equal "#{parent.name} / #{child.name}", child.reload.deleted_path
    assert_equal "#{parent.name} / #{child.name} / #{loose.name}", loose.reload.deleted_path
    assert_equal "#{parent.name} / #{leaf.name}", leaf.reload.deleted_path
    [ child, leaf, loose ].each do |entry|
      assert_equal parent.deleted_at, entry.deleted_at, "#{entry.name} is recycled with the folder"
    end
    assert earlier.reload.deleted_at < parent.deleted_at, 'an item recycled earlier keeps its own time'

    get "/#{team.path}/home/knowledge_base", params: { sub: 'recycle_bin' }
    assert_response :success
    assert_select 'span', text: parent.name, count: 1
    assert_select 'span', { text: leaf.name, count: 0 }, 'the folder is listed as one row'
    assert_select "[data-recycle-row][data-entry-id='#{parent.id}'][data-action='click->kb-tree#toggleRecycleChildren']", count: 1
    assert_select "[data-recycle-row][data-entry-id='#{parent.id}'] [data-action='kb-tree#openRecycleMenu']", count: 1

    # The folder expands to its recycled children — any batch — as rows
    get "#{kb}/entries/#{parent.id}/children", params: { deleted: 1 }
    assert_response :success
    assert_select '[data-recycle-row]', 3, 'the child folder, the leaf and the earlier item; the grandchild waits for the child folder'
    assert_select "[data-recycle-row][data-entry-id='#{child.id}'][data-action='click->kb-tree#toggleRecycleChildren']", count: 1
    assert_includes response.body, I18n.t('knowledge_base.flat.item_count', count: 1)
    get "#{kb}/entries/#{parent.id}/children"
    assert_equal [], response.parsed_body, 'the live tree level stays empty while the folder is recycled'

    put "#{kb}/entries/#{parent.id}/restore", as: :json
    assert_response :success
    assert_nil parent.reload.deleted_at
    [ child, leaf, loose ].each do |entry|
      assert_nil entry.reload.deleted_at, "#{entry.name} comes back with the folder"
      assert_nil entry.deleted_path
    end
    assert_equal [ parent.id, parent.id, child.id ], [ child.parent_id, leaf.parent_id, loose.parent_id ], 'the tree keeps its shape'
    assert earlier.reload.deleted_at.present?, 'an item recycled on its own stays in the recycle bin'
  end

  # Restoring one document from inside a recycled folder brings the folder
  # back as its container only: its other content stays in the bin, now
  # listed at the top level.
  def test_restoring_one_item_inside_a_recycled_folder_brings_the_folder_back_as_its_container
    parent  = folder('itest-container')
    inside  = doc('itest-container-inside')
    sibling = doc('itest-container-sibling')

    sign_in alice
    [ inside, sibling ].each do |entry|
      patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
      assert_response :success
    end
    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success

    put "#{kb}/entries/#{inside.id}/restore", as: :json
    assert_response :success
    assert_nil parent.reload.deleted_at, 'the folder is back'
    assert_equal [ parent.id, nil ], [ inside.reload.parent_id, inside.deleted_at ]
    assert sibling.reload.deleted_at.present?, 'the other content stays in the bin'

    get "/#{team.path}/home/knowledge_base", params: { sub: 'recycle_bin' }
    assert_response :success
    assert_select 'span', text: sibling.name, count: 1
  end

  # Permanent delete from the recycle bin: the entry and its content go.
  def test_purge_deletes_a_recycled_document_for_good
    entry = doc('itest-purge-doc')

    sign_in alice
    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    document_id = entry.target_id

    delete "#{kb}/entries/#{entry.id}/purge", as: :json
    assert_response :success
    assert_equal I18n.t('knowledge_base.messages.purged'), response.parsed_body['message']
    refute team.wiki_entries.exists?(entry.id)
    refute KbDocument.exists?(document_id)
  end

  # A purged folder takes everything recycled under it, whatever batch.
  def test_purge_takes_everything_recycled_under_a_folder
    parent  = folder('itest-purge-parent')
    earlier = doc('itest-purge-earlier')
    leaf    = doc('itest-purge-leaf')

    sign_in alice
    [ earlier, leaf ].each do |entry|
      patch "#{kb}/entries/#{entry.id}/move", params: { target_parent_id: parent.id }, as: :json
      assert_response :success
    end
    delete "#{kb}/entries/#{earlier.id}", as: :json
    assert_response :success
    delete "#{kb}/entries/#{parent.id}", as: :json
    assert_response :success

    delete "#{kb}/entries/#{parent.id}/purge", as: :json
    assert_response :success
    refute team.wiki_entries.where(id: [ parent.id, earlier.id, leaf.id ]).exists?
    refute KbDocument.where(id: [ earlier.target_id, leaf.target_id ]).exists?
  end

  def test_purge_needs_the_delete_permission_and_a_recycled_entry
    entry = doc('itest-purge-denied')
    live  = doc('itest-purge-live')

    sign_in alice
    delete "#{kb}/entries/#{live.id}/purge", as: :json
    assert_response :unprocessable_entity, 'live entries are only ever recycled from the Web'
    assert_nil live.reload.deleted_at

    delete "#{kb}/entries/#{entry.id}", as: :json
    assert_response :success
    sign_in bob
    delete "#{kb}/entries/#{entry.id}/purge", as: :json
    assert_response :unprocessable_entity
    assert entry.reload.deleted_at.present?
  end
end
