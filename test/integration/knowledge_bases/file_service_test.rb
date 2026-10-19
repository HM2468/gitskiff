# frozen_string_literal: true

require_relative '../../test_helper'

class KnowledgeBaseEntryServiceIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-kb-files') }

  def test_lists_and_renames_a_team_knowledge_base_document
    entry = IntegrationTests::Fixtures.kb_doc(team, name: "itest-file-#{SecureRandom.hex(3)}",
                                                   user: administrator)
    service = KnowledgeBases::EntryService.new(team, administrator, scope: 'root', directory: 0)

    assert_includes service.get_entries.map(&:id), entry.id
    assert_includes KnowledgeBases::EntryService.new(team, administrator, parent_id: 0).level.map(&:id), entry.id

    renamed = "#{entry.name}-renamed"
    updated = KnowledgeBases::EntryService.new(team, administrator, name: renamed).update_entry(entry)

    assert_equal renamed, updated.reload.name

    folder = KnowledgeBases::EntryService.new(team, administrator, {}).create_folder(
      name: "itest-folder-#{SecureRandom.hex(3)}", parent_id: 0
    )
    moved = KnowledgeBases::EntryService.new(team, administrator, {}).move_entry(updated, target_parent_id: folder.id)
    assert_equal folder.id, moved.reload.parent_id
    assert_includes KnowledgeBases::EntryService.new(team, administrator, scope: 'root', directory: folder.id)
      .get_entries.map(&:id), updated.id
  end
end
