# frozen_string_literal: true

require_relative '../../test_helper'

class KnowledgeBaseFileServiceIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-kb-files') }

  def test_lists_and_renames_a_team_knowledge_base_document
    entry = IntegrationTests::Fixtures.kb_doc(team, name: "itest-file-#{SecureRandom.hex(3)}",
                                                   user: administrator)
    service = Wikis::FileService.new(administrator, team, scope: 'root', directory: 0)

    assert_includes service.get_files.map(&:id), entry.id
    assert_includes service.level.map(&:id), entry.id

    renamed = "#{entry.name}-renamed"
    updated = Wikis::FileService.new(administrator, team, name: renamed).update_file(entry)

    assert_equal renamed, updated.reload.name
    assert_equal renamed, updated.file.reload.name
  end
end
